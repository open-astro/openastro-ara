import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/simple_monitor_state.dart' show monitorShowingProvider;
import '../../state/alarm/safety_alarm_state.dart';
import '../../state/settings/notifications_settings_state.dart';
import '../../state/simple_messages_state.dart';
import '../../state/simple_mode_state.dart';
import '../../theme/ara_colors.dart';
import '../../widgets/emergency_stop_button.dart' show EmergencyStopButton;
import '../../widgets/safety_alarm.dart';
import '../../widgets/shutdown_window.dart';
import '../../theme/ara_metrics.dart';
import 'simple_message_pills.dart';
import 'simple_shell.dart'
    show kSimpleInset, kSimpleMessagesMaxWidth, simpleTheme;

/// The safety alarm over every screen, each look with its own face:
/// MaterialApp's builder puts it above the Navigator, so a page pushed over
/// the shell can't hide it and losing the shell can't strand it. Simple Mode's
/// message pills go over pushed pages the same way.
class SafetyAlarmLayer extends ConsumerWidget {
  const SafetyAlarmLayer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final simple = ref.watch(simpleModeActiveProvider);
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        // With the shell on top its own pills show; over a pushed page these do.
        // Not over Monitor: its top line carries the message (#1724).
        if (simple &&
            !ref.watch(simpleShellOnTopProvider) &&
            !ref.watch(monitorShowingProvider))
          const _MessagesOverRoutes(),
        // Under the alarm, over every page: it outlives the shell and the look.
        const ShutdownWindow(),
        if (simple) const SimpleSafetyAlarm() else const FullSafetyAlarm(),
      ],
    );
  }
}

/// The message pills over a page pushed on the shell: top left as ever, under
/// its app bar and clear of Back. An Overlay of its own, for the × tooltip.
class _MessagesOverRoutes extends StatelessWidget {
  const _MessagesOverRoutes();

  @override
  // Above the shell, so without its theme unless this layer brings it.
  Widget build(BuildContext context) => Theme(
    data: simpleTheme(Theme.of(context)),
    child: BackdropGroup(
      child: Overlay(
        initialEntries: [
          OverlayEntry(
            builder: (context) {
              final media = MediaQuery.of(context);
              return Stack(
                children: [
                  Positioned(
                    left: kSimpleInset,
                    top: media.padding.top + kToolbarHeight + kSimpleInset,
                    width: math.min(
                      kSimpleMessagesMaxWidth,
                      media.size.width - kSimpleInset * 2,
                    ),
                    child: const Material(
                      type: MaterialType.transparency,
                      child: SimpleMessagePills(maxHeight: double.infinity),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}

/// Simple Mode's safety alarm (unsafe conditions or an emergency stop): the
/// one popup it keeps, as a full-screen warning over everything, immersive
/// view included. The tone follows after the device's silent delay. Silence
/// stops the sound and closes it (the full UI keeps its dialog,
/// [FullSafetyAlarm]).
class SimpleSafetyAlarm extends StatelessWidget {
  const SimpleSafetyAlarm({super.key});

  @override
  Widget build(BuildContext context) => SafetyAlarm(
    scrim: AraColors.alarmScrim,
    builder: (context, alarm) => _SimpleAlarmFace(alarm: alarm),
  );
}

class _SimpleAlarmFace extends ConsumerWidget {
  const _SimpleAlarmFace({required this.alarm});

  final SafetyAlarmState alarm;

  @override
  Widget build(BuildContext context, WidgetRef ref) => SafeArea(
    key: const Key('simple-safety-alarm'),
    child: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AraSpace.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AraSpace.s12,
          children: [
            const Icon(
              Icons.error,
              size: 72,
              color: AraColors.accentError,
            ),
            Text(
              context.l10n.safetyAlertTitle,
              style: kSimpleText.copyWith(
                fontSize: 26,
                fontWeight: FontWeight.w600,
                letterSpacing: 1,
                color: AraColors.textPrimary,
              ),
            ),
            Text(
              alarm.reason.isEmpty
                  ? context.l10n.safetyUnsafe
                  : alarm.reason,
              textAlign: TextAlign.center,
              style: kSimpleText.copyWith(
                fontSize: 16,
                color: AraColors.errorText,
              ),
            ),
            Text(
              // Pending: the silent delay (or the tone is muted).
              alarm.ringing
                  ? context.l10n.safetyRinging
                  : context.l10n.safetySilenceBefore,
              style: kSimpleText.copyWith(
                color: AraColors.textSecondary,
              ),
            ),
            // §41.1 — a phone: the sound and vibration note (not with Sound
            // alert off: muted, it neither rings nor vibrates; not loaded
            // from the rig, it rings).
            if (ref.watch(companionModeProvider) &&
                ref.watch(notificationsSettingsProvider).value?.soundAlert !=
                    false)
              Text(
                context.l10n.safetyAlarmPhoneNote,
                textAlign: TextAlign.center,
                style: kSimpleText.copyWith(color: AraColors.textSecondary),
              ),
            // Emergency Abort is the STOP hold (2 s), never a tap. At least
            // Silence's width; grows with larger text.
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 220),
              child: EmergencyStopButton(
                key: const Key('simple-safety-abort'),
                simple: true,
                label: context.l10n.safetyAlarmEmergencyAbort,
              ),
            ),
            const SizedBox(height: AraSpace.s8),
            SilenceFirst(
              child: FilledButton(
                key: const Key('simple-safety-silence'),
                style: FilledButton.styleFrom(
                  backgroundColor: AraColors.accentError,
                  foregroundColor: AraColors.textPrimary,
                  minimumSize: const Size(220, 56),
                  textStyle: const TextStyle(
                    // Large text (20 px bold): passes 3:1 on Fault Red, where 16 px didn't pass 4.5:1.
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: ref.read(safetyAlarmProvider.notifier).silence,
                child: Text(context.l10n.safetySilence),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
