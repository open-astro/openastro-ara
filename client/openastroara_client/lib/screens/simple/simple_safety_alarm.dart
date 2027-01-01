import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/simple_monitor_state.dart' show monitorShowingProvider;
import '../../state/alarm/alarm_sound_state.dart';
import '../../state/alarm/safety_alarm_state.dart';
import '../../state/settings/notifications_settings_state.dart';
import '../../state/simple_messages_state.dart';
import '../../state/simple_mode_state.dart';
import '../../theme/ara_colors.dart';
import '../../widgets/alarm_sound_text.dart';
import '../../widgets/emergency_stop_button.dart' show EmergencyStopButton;
import '../../widgets/safety_alarm.dart';
import '../../widgets/shutdown_window.dart';
import '../../widgets/stop_under_windows.dart' show simpleStopOverProvider;
import '../../theme/ara_metrics.dart';
import 'phone_page.dart' show phonePageBar;
import 'simple_message_pills.dart';
import 'simple_shell.dart'
    show
        kSimpleInset,
        kSimpleMessagesMaxWidth,
        kSimpleStopSize,
        simpleRailScale,
        simpleTheme;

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
    final covered = ref.watch(
      simpleStopOverProvider.select((over) => over != null),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        // With the shell on top its own pills show; over a pushed page these do.
        // Not over Monitor: its top line carries the message (#1724). Over a
        // window and the flip alert always, or their buttons would be under it.
        if (simple &&
            (covered ||
                !ref.watch(simpleShellOnTopProvider) &&
                    !ref.watch(monitorShowingProvider)))
          const _MessagesOverRoutes(),
        // Under the alarm, over every page: it outlives the shell and the look.
        const ShutdownWindow(),
        if (simple) const SimpleSafetyAlarm() else const FullSafetyAlarm(),
      ],
    );
  }
}

/// Tells whether a dialog or a bottom sheet is the screen on top. Its buttons
/// are at the bottom, so there a phone's messages show at the top.
class PopupOnTopObserver extends NavigatorObserver {
  final onTop = ValueNotifier(false);
  final _routes = <Route<dynamic>>[];

  void _tell() {
    // A frame late: a route can change while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final top = _routes.lastOrNull;
      onTop.value = top is RawDialogRoute || top is ModalBottomSheetRoute;
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    _tell();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      didRemove(route, previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _tell();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (newRoute != null && at >= 0) _routes[at] = newRoute;
    _tell();
  }
}

final popupOnTopObserver = PopupOnTopObserver();

/// The message pills over a page pushed on the shell: top left as ever, under
/// its app bar and clear of Back; on a phone, where they would cover the page's
/// own controls, one line beside Stop ([SimpleMessageFold]), upright over the
/// page's bar, or at the top over a dialog. An Overlay of its own, for the × tooltip.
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
            builder: (_) => ListenableBuilder(
              listenable: Listenable.merge([
                popupOnTopObserver.onTop,
                phonePageBar,
              ]),
              builder: (_, _) => _RoutePills(
                overPopup:
                    popupOnTopObserver.onTop.value ||
                    (phonePageBar.value?.sheet ?? false),
                bar: phonePageBar.value?.height,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _RoutePills extends ConsumerStatefulWidget {
  const _RoutePills({required this.overPopup, this.bar});

  /// Over a dialog or one of a page's own sheets.
  final bool overPopup;

  /// How high the bar under an upright phone's page is; null: no such page.
  final double? bar;

  @override
  ConsumerState<_RoutePills> createState() => _RoutePillsState();
}

class _RoutePillsState extends ConsumerState<_RoutePills> {
  final _fold = SimpleMessageFold();

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final messages = ref.watch(simpleMessagesProvider);
    final notifier = ref.read(simpleMessagesProvider.notifier);
    final open = _fold.opened(
      messages,
      folds: true,
      foldedTo: notifier.foldedTo,
    );
    final top = media.padding.top + kToolbarHeight + kSimpleInset;
    // Level with the page's Stop (PageWithStop), and clear of it; over it once
    // opened, when large text leaves too little room beside it.
    final stop = kSimpleStopSize * simpleRailScale(context);
    final beside =
        media.size.width - media.padding.horizontal - AraSpace.s12 * 3 - stop;
    final above = open && beside < 240;
    // The strip beside or under a window, for STOP ([StopUnderWindows]).
    final strip =
        ref.watch(simpleStopOverProvider)?.strip ?? EdgeInsets.zero;
    final popup = widget.overPopup || strip != EdgeInsets.zero;
    final popupTop = media.padding.top + AraSpace.s8;
    // Upright the bar fills the whole row: the line stands over it.
    final bar = widget.bar;
    final bottom =
        math.max(media.padding.bottom, media.viewInsets.bottom) +
        (bar ?? AraSpace.s8) +
        (bar != null
            ? 0
            : above
            ? stop + AraSpace.s8
            : open || popup
            ? 0
            : math.max(0, (stop - kSimpleMessageHeight) / 2));
    final view = math.max(
      kSimpleMessageHeight,
      media.size.height -
          math.max(bottom, strip.bottom) -
          (popup ? popupTop : top),
    );
    final pills = Material(
      type: MaterialType.transparency,
      child: SimpleMessagePills(
        maxHeight: double.infinity,
        viewHeight: view,
        folded: !open,
        onFold: () => setState(
          open ? () => _fold.close(notifier, messages) : _fold.open,
        ),
      ),
    );
    return Stack(
      children: [
        Positioned(
          left: media.padding.left + AraSpace.s12,
          right:
              math.max(media.padding.right, strip.right) +
              AraSpace.s12 +
              (above || popup || bar != null ? 0 : AraSpace.s12 + stop),
          top: popup ? popupTop : null,
          bottom: popup ? null : bottom,
          child: Align(
            alignment: popup ? Alignment.topLeft : Alignment.bottomLeft,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: kSimpleMessagesMaxWidth,
                maxHeight: view,
              ),
              child: SingleChildScrollView(child: pills),
            ),
          ),
        ),
      ],
    );
  }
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
              safetyAlarmText(context.l10n, alarm),
              textAlign: TextAlign.center,
              style: kSimpleText.copyWith(
                fontSize: 16,
                color: AraColors.errorText,
              ),
            ),
            if (!alarm.quiet)
              Text(
                // Pending: the silent delay (or the tone is muted).
                switch (ref.watch(alarmSilentReasonProvider)) {
                  final silent? => alarmSoundText(context.l10n, silent),
                  null when alarm.ringing => context.l10n.safetyRinging,
                  null => context.l10n.safetySilenceBefore,
                },
                textAlign: TextAlign.center,
                style: kSimpleText.copyWith(
                  color: AraColors.textSecondary,
                ),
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
            // §41.1 — a phone: the sound and vibration note (not with Sound
            // alert off: muted, it neither rings nor vibrates; not loaded
            // from the rig, it rings). Under the buttons: it may not push Silence
            // out of view.
            if (!alarm.quiet &&
                ref.watch(companionModeProvider) &&
                ref.watch(notificationsSettingsProvider).value?.soundAlert !=
                    false)
              Text(
                ref.watch(alarmSilentReasonProvider) == null
                    ? context.l10n.safetyAlarmPhoneNote
                    : context.l10n.safetyAlarmPhoneNoteSilent,
                key: const Key('simple-safety-phone-note'),
                textAlign: TextAlign.center,
                style: kSimpleText.copyWith(color: AraColors.textSecondary),
              ),
          ],
        ),
      ),
    ),
  );
}
