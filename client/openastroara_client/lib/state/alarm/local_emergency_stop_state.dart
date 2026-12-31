import 'dart:async';

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// When Emergency Stop was last pressed on this device: the safety alarm stays
/// quiet for a stop its own user just pressed, in both looks (the stop's own
/// summary says what happened).
class LocalEmergencyStopNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;

  void pressed() => state = DateTime.now();

  /// Pressed here within the last minute.
  bool get recent =>
      state != null &&
      DateTime.now().difference(state!) < const Duration(minutes: 1);
}

final localEmergencyStopProvider =
    NotifierProvider<LocalEmergencyStopNotifier, DateTime?>(
      LocalEmergencyStopNotifier.new,
    );

/// Emergency Stop was pressed here while a start was on its way: it starts
/// nothing.
class StoppedMeanwhile implements Exception {
  const StoppedMeanwhile();
}

/// A stop is on its way: one at a time, whichever control sent it.
class EmergencyStopInFlight extends Notifier<bool> {
  @override
  bool build() => false;

  /// Takes the last stop's failure off the screen.
  VoidCallback? _clearFailure;

  /// A new stop is sent: what the last one said of its failure is over.
  void begin() {
    _clearFailure?.call();
    _clearFailure = null;
    state = true;
  }

  /// It has its answer; [clearFailure] takes the message of a failed one away.
  void end([VoidCallback? clearFailure]) {
    _clearFailure = clearFailure;
    state = false;
  }
}

final emergencyStopInFlightProvider =
    NotifierProvider<EmergencyStopInFlight, bool>(EmergencyStopInFlight.new);

/// Whether a finger is on an Emergency Stop. A window that opens ends every
/// press on the page under it, the hold on Emergency Stop too, so one that Ara
/// opens by itself waits for [released].
class EmergencyStopHeld extends Notifier<bool> {
  final _buttons = <Object>{};
  var _released = Completer<void>();

  @override
  bool build() => false;

  /// [button] has a finger on it, or has none any more.
  void set(Object button, {required bool held}) {
    held ? _buttons.add(button) : _buttons.remove(button);
    if (!ref.mounted) return;
    state = _buttons.isNotEmpty;
    if (state) return;
    _released.complete();
    _released = Completer<void>();
  }

  /// Completes once no finger is on Emergency Stop, at once when none is.
  Future<void> released() async {
    while (ref.mounted && state) {
      await _released.future;
    }
  }
}

final emergencyStopHeldProvider = NotifierProvider<EmergencyStopHeld, bool>(
  EmergencyStopHeld.new,
);
