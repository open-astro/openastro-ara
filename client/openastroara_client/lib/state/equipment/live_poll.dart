import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'equipment_device_state.dart' show EquipmentDeviceNotifier;

/// The slow read of a connected guider or switch that a screen shows (#2502).
/// Nothing tells the app that one went silent: only a read that fails does.
///
/// It counts from the last read, so a faster poll of the same device leaves
/// nothing for it to do.
class LivePoll {
  LivePoll(this._read, {required this._connected});

  final void Function() _read;

  /// Whether the last status, however old, is of a connected device.
  final bool Function() _connected;

  /// Null until [follow]: nothing is polled before.
  Ref? _ref;
  Timer? _next;
  bool _overdue = false;

  /// Follows the listeners of [ref], from each build of its notifier.
  void follow(Ref ref) {
    _ref = ref;
    ref.onDispose(_stop);
    // Only what was missed: a provider that builds again leaves and comes back
    // at each new status, and would ask for the next one without end.
    ref.onResume(() {
      // Deferred: a life-cycle callback may not read a provider.
      if (_overdue) scheduleMicrotask(_readIfShown);
    });
  }

  /// A read ended, well or not: the next one is due.
  void again() {
    _stop();
    if (!_mounted || !_connected()) return;
    _next = Timer(EquipmentDeviceNotifier.livePollInterval, _readIfShown);
  }

  bool get _mounted => _ref?.mounted ?? false;

  void _readIfShown() {
    if (!_mounted) return;
    _overdue = _ref!.isPaused;
    if (!_overdue) _read();
  }

  void _stop() {
    _next?.cancel();
    _overdue = false;
  }
}
