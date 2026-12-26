import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../models/dome_status.dart';
import 'device_command_state.dart';
import 'dome_shutter_state.dart';
import 'dome_state.dart';

enum DomeMove { open, close, park, home, turn }

/// What a dome command asks for: a move, and the azimuth a turn goes to.
@immutable
class DomeTarget {
  const DomeTarget._(this.move) : azimuthDeg = null;
  const DomeTarget.turn(double this.azimuthDeg) : move = DomeMove.turn;

  static const open = DomeTarget._(DomeMove.open);
  static const close = DomeTarget._(DomeMove.close);
  static const park = DomeTarget._(DomeMove.park);
  static const home = DomeTarget._(DomeMove.home);

  final DomeMove move;
  final double? azimuthDeg;

  /// The shutter moves, not the dome.
  bool get isShutter => move == DomeMove.open || move == DomeMove.close;

  @override
  bool operator ==(Object other) =>
      other is DomeTarget &&
      other.move == move &&
      other.azimuthDeg == azimuthDeg;

  @override
  int get hashCode => Object.hash(move, azimuthDeg);
}

/// A dome move, for both presentations (ADR 0013).
class DomeCommandNotifier
    extends DeviceCommandNotifier<DomeTarget, DomeStatus> {
  /// The azimuth moved less than this reads as not turning; within
  /// [_landedTolerance] of the target is on it.
  static const _motionTolerance = 0.1;
  static const _landedTolerance = 2.0;

  // The dome as it read when the command was sent.
  DomeStatus? _atSend;

  @override
  ProviderListenable<AsyncValue<DomeStatus?>> get device => domeProvider;

  @override
  Future<bool> send(DomeTarget target) async {
    _atSend = ref.read(domeProvider).value;
    final dome = ref.read(domeProvider.notifier);
    if (target.isShutter) return _sendShutter(dome, target);
    return switch (target.move) {
      DomeMove.park => dome.park(),
      DomeMove.home => dome.findHome(),
      _ => dome.slew(target.azimuthDeg!),
    };
  }

  /// The shutter's own clock runs from the command, unless it was not taken.
  Future<bool> _sendShutter(DomeNotifier dome, DomeTarget target) async {
    final shutter = ref.read(domeShutterProvider.notifier)..asked();
    var taken = false;
    try {
      return taken = await (target.move == DomeMove.open
          ? dome.openShutter()
          : dome.closeShutter());
    } finally {
      if (!taken) shutter.cancelAsk();
    }
  }

  @override
  Future<void> refresh() => ref.read(domeProvider.notifier).refresh();

  // A faulted shutter hides the rest of what the dome does, so only a new fault
  // ends the move: opening or closing again is how the user clears an old one.
  @override
  bool gone(DomeStatus? s) =>
      s == null ||
      !s.isConnected ||
      s.deviceId != _atSend?.deviceId ||
      (_faulted(s) && !_faulted(_atSend!));

  static bool _faulted(DomeStatus s) => s.runtimeState == 'error';

  @override
  bool moving(DomeStatus s) => s.isBusy;

  /// A fast dome can move between two reads: what was asked about reads
  /// different then.
  @override
  bool motionSeen(DomeStatus s, DomeTarget target) {
    final before = _atSend;
    if (s.isBusy) return true;
    if (before == null) return false;
    if (target.isShutter) {
      if (_faulted(s)) return false; // reads closed, wherever the shutter is
      return _faulted(before)
          ? s.shutterOpen == (target.move == DomeMove.open)
          : s.shutterOpen != before.shutterOpen;
    }
    final now = s.azimuthDeg;
    final then = before.azimuthDeg;
    return s.parked != before.parked ||
        s.atHome != before.atHome ||
        (now != null && then != null && _apart(now, then) > _motionTolerance);
  }

  @override
  bool landed(DomeStatus s, DomeTarget target, {required bool motionSeen}) {
    if (!motionSeen || s.isBusy) return false;
    return switch (target.move) {
      DomeMove.open => s.shutterOpen,
      DomeMove.close => !s.shutterOpen && !_faulted(s),
      DomeMove.park => s.parked,
      DomeMove.home => s.atHome,
      DomeMove.turn =>
        s.azimuthDeg != null &&
            _apart(s.azimuthDeg!, target.azimuthDeg!) <= _landedTolerance,
    };
  }

  /// Degrees between two azimuths, the short way round through 0.
  static double _apart(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  @override
  Duration firstStall(DomeTarget target) => const Duration(seconds: 3);

  // DomeService.Mediator.cs MovePolicy HardTimeout, 5 min.
  @override
  Duration backstop(DomeTarget target) => const Duration(seconds: 300);

  // A dome takes minutes and its window closes in between.
  @override
  bool get pausesWithoutListeners => false;
}

/// Kept alive: "Parking…" is still there when the Dome window opens again.
final domeCommandProvider =
    NotifierProvider<DomeCommandNotifier, DeviceCommand<DomeTarget>>(
      DomeCommandNotifier.new,
    );
