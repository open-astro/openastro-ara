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
