import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../state/alarm/alarm_sound_state.dart';
import '../state/alarm/safety_alarm_state.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import 'alarm_sound_text.dart';
import 'emergency_stop_button.dart'
    show EmergencyStopButton, emergencyStopInFlightProvider;
import 'keyboard_keeper.dart';

/// What the alarm is for, and since when the conditions are unsafe.
String safetyAlarmText(AppLocalizations l10n, SafetyAlarmState alarm) {
  final reason = alarm.reason.isEmpty ? l10n.safetyUnsafe : alarm.reason;
  final since = alarm.since?.toLocal();
  if (since == null) return reason;
  final time = DateUtils.isSameDay(since, DateTime.now())
      ? DateFormat.Hm(l10n.localeName)
      : DateFormat.MMMd(l10n.localeName).add_Hm();
  return '$reason\n${l10n.deviceUnsafeSince(time.format(since))}';
}

/// §35.5 — the safety alarm over every page, in either look. It goes into the
/// layer above the Navigator (`SafetyAlarmLayer`), not into a route or a
/// shell: no page covers it, and it outlives the shell that a lost rig link
/// takes down, so Silence always works. It shows at once, before the tone,
/// and for as long as the alarm stands. [builder] draws the look's own face.
class SafetyAlarm extends ConsumerStatefulWidget {
  const SafetyAlarm({super.key, required this.scrim, required this.builder});

  /// What covers the app behind the alarm.
  final Color scrim;

  /// The face puts its Silence button in a [SilenceFirst].
  final Widget Function(BuildContext context, SafetyAlarmState alarm) builder;

  @override
  ConsumerState<SafetyAlarm> createState() => _SafetyAlarmState();
}

class _SafetyAlarmState extends ConsumerState<SafetyAlarm>
    with WidgetsBindingObserver {
  // The shell already holds the focus, so autofocus wouldn't move it: the
  // alarm takes it when it shows. No button has it: a space or Enter that was
  // meant for the page must not silence an alarm nobody has seen.
  final _scope = FocusScopeNode(debugLabel: 'Safety alarm');
  late final KeyboardKeeper _keyboard;

  /// The stop on its way was pressed on this alarm.
  bool _stopping = false;

  /// Fingers on the alarm: it stays for as long as one holds the stop, also
  /// when the conditions turn safe meanwhile.
  int _touches = 0;

  void _touched(int change) {
    if (mounted) setState(() => _touches += change);
  }

  static bool _active(SafetyAlarmState? alarm) => alarm?.showing ?? false;

  @override
  void initState() {
    super.initState();
    _keyboard = KeyboardKeeper(
      _scope,
      up: () => ref.read(safetyAlarmShowingProvider),
    );
    WidgetsBinding.instance.addObserver(this);
    // Already up when the look changed.
    if (_active(ref.read(safetyAlarmProvider))) _takeFocus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _keyboard.dispose();
    _scope.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Its link may have slept, and missed what happened.
    unawaited(ref.read(safetyAlarmProvider.notifier).readFromRig());
  }

  void _takeFocus() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _scope.requestFocus();
  });

  @override
  Widget build(BuildContext context) {
    ref.listen(safetyAlarmProvider, (prev, next) {
      if (_active(next) && !_active(prev)) _takeFocus();
    });
    // Emergency Stop pressed on the alarm: its user is here, and what the stop
    // did (or could not do) has to be read, so the alarm makes way for it.
    ref.listen(emergencyStopInFlightProvider, (_, onItsWay) {
      if (onItsWay) {
        _stopping = _active(ref.read(safetyAlarmProvider));
      } else if (_stopping) {
        _stopping = false;
        ref.read(safetyAlarmProvider.notifier).silence();
      }
    });
    final alarm = ref.watch(safetyAlarmProvider);
    if (!_active(alarm) && _touches == 0) return const SizedBox.shrink();
    return Positioned.fill(
      // Screen readers and the keyboard stay on the alarm: nothing behind it
      // is read or reachable until it's silenced.
      // Its own focus scope: Tab cycles within the alarm instead of reaching
      // the controls under the veil, and starts on Silence.
      child: NoArrowKeys(
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: FocusScope(
            node: _scope,
            child: BlockSemantics(
              child: Semantics(
                liveRegion: true,
                label: context.l10n.safetyAlertSemantics,
                child: Listener(
                  onPointerDown: (_) => _touched(1),
                  onPointerUp: (_) => _touched(-1),
                  onPointerCancel: (_) => _touched(-1),
                  child: Material(
                    color: widget.scrim,
                    child: widget.builder(context, alarm),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The alarm's Silence button: the first Tab reaches it, before the stop.
class SilenceFirst extends StatelessWidget {
  const SilenceFirst({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      FocusTraversalOrder(order: const NumericFocusOrder(0), child: child);
}

/// The full UI's face of the alarm: its dialog.
class FullSafetyAlarm extends ConsumerWidget {
  const FullSafetyAlarm({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => SafetyAlarm(
    scrim: AraColors.dialogScrim,
    builder: (context, alarm) => AlertDialog(
      key: const Key('full-safety-alarm'),
      icon: const Icon(
        Icons.notifications_active,
        color: AraColors.accentError,
        size: 32,
      ),
      title: Text(context.l10n.safetyAlertTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AraSpace.s12,
        children: [
          Text(safetyAlarmText(context.l10n, alarm)),
          if (ref.watch(alarmSilentReasonProvider) case final silent?)
            Text(alarmSoundText(context.l10n, silent)),
        ],
      ),
      actions: [
        // The tall one: the status bar's is too thin to hold at 3 a.m., and it
        // asks a keyboard to confirm in a dialog, which has no Navigator here.
        const EmergencyStopButton(simple: true),
        SilenceFirst(
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AraColors.accentError,
            ),
            onPressed: ref.read(safetyAlarmProvider.notifier).silence,
            child: Text(context.l10n.safetySilence),
          ),
        ),
      ],
    ),
  );
}
