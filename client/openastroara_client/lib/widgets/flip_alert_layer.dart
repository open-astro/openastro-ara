import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/alarm/alarm_sound_state.dart';
import '../state/alarm/flip_alert_state.dart';
import '../state/alarm/safety_alarm_state.dart';
import '../state/equipment/mount_state.dart';
import '../state/launch_gate_state.dart';
import '../state/shutdown_state.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import '../util/friendly_error.dart';
import 'alarm_sound_text.dart';
import 'imaging/flip_timer_banner.dart' show formatFlipClock;
import 'keyboard_keeper.dart';
import 'window_observer.dart';

/// #1589 — shows the [flipAlertProvider] Prompt over every screen of both
/// shells. MaterialApp's builder puts it above the Navigator, so a pushed page
/// or an open dialog can't hide it, and it never shares the dialogs' pops.
class FlipAlertLayer extends ConsumerStatefulWidget {
  const FlipAlertLayer({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<FlipAlertLayer> createState() => _FlipAlertLayerState();
}

class _FlipAlertLayerState extends ConsumerState<FlipAlertLayer> {
  // The alert listens to the safety alarm, which must not start before a shell
  // is there to show it. Once entered it stays: a lost link sends the full UI
  // back to the profile screen, where an alert that is up must not vanish.
  bool _entered = false;

  @override
  Widget build(BuildContext context) {
    final inShell = ref.watch(profileGatePassedProvider);
    _entered = _entered || inShell;
    final alert = _entered ? ref.watch(flipAlertProvider) : null;
    // One at a time: the safety alarm lies above this layer, in either look.
    final covered = alert != null && ref.watch(safetyAlarmShowingProvider);
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (alert != null && !covered) _FlipAlertPopup(alert: alert),
      ],
    );
  }
}

class _FlipAlertPopup extends ConsumerStatefulWidget {
  const _FlipAlertPopup({required this.alert});

  final FlipAlert alert;

  @override
  ConsumerState<_FlipAlertPopup> createState() => _FlipAlertPopupState();
}

class _FlipAlertPopupState extends ConsumerState<_FlipAlertPopup> {
  // The popup takes the keyboard, but no button of it: a key meant for the
  // screen underneath must neither stop the run nor close the warning.
  final _focus = FocusScopeNode(debugLabel: 'Flip alert');
  late final KeyboardKeeper _keyboard;
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    // The safety alarm and the shut down window lie above it and keep the
    // keyboard themselves: two keepers at once would take it from each other
    // without end.
    _keyboard = KeyboardKeeper(
      _focus,
      up: () =>
          ref.read(flipAlertProvider) != null &&
          !ref.read(safetyAlarmShowingProvider) &&
          !ref.read(shutdownProvider).open,
    );
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    windowObserver.alertUp = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    windowObserver.alertUp = false;
    _tick.cancel();
    _keyboard.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final alert = widget.alert;
    final coming = alert.stage == FlipAlertStage.coming;
    final stopped = alert.stage == FlipAlertStage.stopped;
    final mount = stopped ? ref.watch(mountProvider).value : null;
    final movesAt = alert.movesAt;
    final silent = coming ? ref.watch(alarmSilentReasonProvider) : null;

    void Function()? on(FlipAlertAction action) => alert.busy
        ? null
        : () => unawaited(ref.read(flipAlertProvider.notifier).act(action));
    final action = switch (alert.failed) {
      FlipAlertAction.stopTracking => l10n.flipAlertActionStopTracking,
      FlipAlertAction.park => l10n.flipAlertActionPark,
      _ => l10n.planActionStop,
    };

    final big = FilledButton.styleFrom(
      backgroundColor: AraColors.accentError,
      foregroundColor: AraColors.onFill,
      minimumSize: const Size(0, 56),
      textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
    );
    final quiet = OutlinedButton.styleFrom(
      foregroundColor: AraColors.textPrimary,
      minimumSize: const Size(0, 48),
      side: const BorderSide(color: AraColors.border),
    );
    const body = TextStyle(fontSize: 15, color: AraColors.textPrimary);

    return Positioned.fill(
      key: const Key('flip-alert'),
      child: FocusScope(
        node: _focus,
        // No key reaches a button: an arrow or Tab and then Enter would press
        // it. A tap and a screen reader do.
        child: ExcludeFocus(
        child: BlockSemantics(
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ModalBarrier(dismissible: false, color: AraColors.barrierPalette),
              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(AraSpace.s24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Material(
                        color: AraColors.bgPanel,
                        elevation: 12,
                        borderRadius: BorderRadius.circular(AraRadius.pill),
                        child: Padding(
                          padding: const EdgeInsets.all(AraSpace.s24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: AraSpace.s12,
                            children: [
                              const Icon(
                                Icons.warning_amber_rounded,
                                size: 48,
                                color: AraColors.accentWarning,
                              ),
                              // Spoken when it changes; the countdown is not.
                              Semantics(
                                liveRegion: true,
                                header: true,
                                child: Text(
                                  switch (alert.stage) {
                                    FlipAlertStage.coming => l10n.flipAlertTitle,
                                    FlipAlertStage.stopping => l10n.flipAlertStopping,
                                    FlipAlertStage.stopped => l10n.flipAlertStopped,
                                  },
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w600,
                                    color: AraColors.textPrimary,
                                  ),
                                ),
                              ),
                              if (!stopped && !alert.flipOff)
                                Text(
                                  alert.moving
                                      ? l10n.flipAlertMoving
                                      : movesAt == null
                                      ? l10n.flipAlertMovesSoon
                                      : l10n.flipAlertMovesIn(
                                          formatFlipClock(movesAt.difference(clock.now())),
                                        ),
                                  key: const Key('flip-alert-countdown'),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w700,
                                    color: AraColors.accentWarning,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                              if (coming)
                                Text(
                                  l10n.flipAlertWhy,
                                  textAlign: TextAlign.center,
                                  style: body,
                                ),
                              if (silent != null)
                                Text(
                                  alarmSoundText(l10n, silent),
                                  textAlign: TextAlign.center,
                                  style: body,
                                ),
                              if (stopped)
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    switch (alert.mount) {
                                      FlipAlertMount.tracking => l10n.flipAlertTrackingAgain,
                                      FlipAlertMount.trackingStopped =>
                                        l10n.flipAlertTrackingStopped,
                                      FlipAlertMount.parking => l10n.flipAlertParking,
                                    },
                                    textAlign: TextAlign.center,
                                    style: body,
                                  ),
                                ),
                              if (alert.failure case final failure?)
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    friendlyError(l10n, failure, action: action),
                                    key: const Key('flip-alert-failure'),
                                    textAlign: TextAlign.center,
                                    style: body.copyWith(color: AraColors.errorText),
                                  ),
                                ),
                              if (coming) ...[
                                FilledButton(
                                  key: const Key('flip-alert-stop'),
                                  style: big,
                                  onPressed: on(FlipAlertAction.stopRun),
                                  child: Text(l10n.flipAlertStopRun),
                                ),
                                OutlinedButton(
                                  key: const Key('flip-alert-keep'),
                                  style: quiet,
                                  onPressed: on(FlipAlertAction.keepGoing),
                                  child: Text(l10n.flipAlertKeepGoing),
                                ),
                              ],
                              if (stopped &&
                                  alert.mount == FlipAlertMount.tracking &&
                                  mount?.capabilities?.canSetTracking != false)
                                OutlinedButton(
                                  key: const Key('flip-alert-stop-tracking'),
                                  style: quiet,
                                  onPressed: on(FlipAlertAction.stopTracking),
                                  child: Text(l10n.flipAlertStopTracking),
                                ),
                              // As the Mount panel: no park from a position the
                              // rig does not trust.
                              if (stopped &&
                                  alert.mount != FlipAlertMount.parking &&
                                  mount?.capabilities?.canPark != false &&
                                  !(mount?.positionUnverified ?? false))
                                OutlinedButton(
                                  key: const Key('flip-alert-park'),
                                  style: quiet,
                                  onPressed: on(FlipAlertAction.park),
                                  child: Text(l10n.devicePark),
                                ),
                              if (!coming)
                                OutlinedButton(
                                  key: const Key('flip-alert-close'),
                                  style: quiet,
                                  onPressed: on(FlipAlertAction.close),
                                  child: Text(
                                    MaterialLocalizations.of(context).closeButtonLabel,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}
