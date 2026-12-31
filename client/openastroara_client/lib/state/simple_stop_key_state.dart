import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import 'alarm/safety_alarm_state.dart';
import 'app_locale_state.dart';
import 'sequencer/sequence_list_state.dart' show sequenceRunStateProvider;
import 'simple_messages_state.dart';
import 'simple_run_state.dart';

/// Simple Mode's stop key, ⌘. or Ctrl+., on every screen (#2500): the first
/// press asks, a second within 3 s stops the plan that runs (the keyboard's
/// stand-in for Stop plan… in Plan's panel, #1911). The state is the question
/// while it waits.
class SimpleStopKey extends Notifier<int?> {
  Timer? _disarm;

  @override
  int? build() {
    ref.onDispose(() => _disarm?.cancel());
    return null;
  }

  /// Whether [event] is one press of the key. A key held down is one press. It
  /// types nothing, so a text field has no use for it.
  static bool pressed(KeyEvent event) =>
      event is KeyDownEvent &&
      event.logicalKey == LogicalKeyboardKey.period &&
      HardwareKeyboard.instance.isMetaPressed !=
          HardwareKeyboard.instance.isControlPressed &&
      !HardwareKeyboard.instance.isAltPressed &&
      !HardwareKeyboard.instance.isShiftPressed;

  /// True when there was a plan to ask about or to stop.
  bool press() {
    // The alarm has the keyboard, and only Silence answers there.
    if (ref.read(safetyAlarmShowingProvider)) return false;
    final messages = ref.read(simpleMessagesProvider.notifier);
    final asked = state;
    _end(messages);
    final phase = simpleRunPhase(
      ref.read(simpleRunProvider),
      ref.read(sequenceRunStateProvider).value,
    );
    if (phase != SimpleRunPhase.imaging &&
        phase != SimpleRunPhase.pausing &&
        phase != SimpleRunPhase.paused) {
      return false;
    }
    if (asked != null) {
      unawaited(ref.read(simpleRunProvider.notifier).stop());
      return true;
    }
    final mac = const {
      TargetPlatform.macOS,
      TargetPlatform.iOS,
    }.contains(defaultTargetPlatform);
    state = messages.show(
      SimpleMessageKind.question,
      l10nFor(
        ref.read(appLocaleProvider),
      ).shellStopAgain(mac ? '⌘.' : 'Ctrl+.'),
      urgent: true,
    );
    _disarm = Timer(const Duration(seconds: 3), () => _end(messages));
    return true;
  }

  void _end(SimpleMessagesNotifier messages) {
    _disarm?.cancel();
    if (state case final asked?) messages.dismiss(asked);
    state = null;
  }
}

final simpleStopKeyProvider = NotifierProvider<SimpleStopKey, int?>(
  SimpleStopKey.new,
);
