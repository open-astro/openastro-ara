import 'dart:async';

import 'equipment_device_state.dart' show EquipmentDeviceNotifier;

/// The one rule for when failed reads make a device's status old (#2502):
/// [limit] in a row. Fewer are a blip, and the screen keeps what it has.
class MissedReads {
  /// [readAgain] asks for the next read after a failed one, for a device that
  /// nothing else is sure to read again. Without it the device has its own poll.
  MissedReads([this._readAgain]);

  static const limit = 4;

  final void Function()? _readAgain;
  int _count = 0;
  Timer? _next;

  /// A read failed. Returns whether the status is old now: at once when there
  /// was no status of a connected device to keep ([known]).
  bool missed({required bool known}) {
    _count++;
    final old = !known || _count >= limit;
    _next?.cancel();
    if (_readAgain case final read?) {
      // Soon while the status may still be right, slowly once it is old.
      _next = Timer(
        old
            ? EquipmentDeviceNotifier.livePollInterval
            : EquipmentDeviceNotifier.settleInterval,
        read,
      );
    }
    return old;
  }

  /// A read came in, or there is nothing left to read.
  void clear() {
    _count = 0;
    _next?.cancel();
  }
}
