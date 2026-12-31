import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/focus/filter_offset_calibration_state.dart';

import '../../l10n/l10n.dart';
import '../../state/focus/autofocus_live_state.dart';
import '../../state/focus/bahtinov_focus_state.dart';
import '../../state/focus/guide_focus_state.dart';
import '../../state/simple_messages_state.dart';
import '../../widgets/focus/focusing_pane.dart' show MainFocusCard;
import '../../state/simple_preflight_state.dart';
import 'companion_portrait_shell.dart' show simpleSideways;
import 'simple_focus_frame.dart';
import 'simple_focus_panel.dart';
import 'simple_screen.dart';

/// Focus: the focus panel, its shutter, Auto/Manual/Offsets/Guide on the chip.
class SimpleFocusScreen extends SimpleScreen {
  const SimpleFocusScreen();

  @override
  SimpleModeScreen get id => SimpleModeScreen.focus;

  @override
  SimpleStatusOrigin get origin => SimpleStatusOrigin.focus;

  @override
  Widget panel(SimpleScreenHost host) => const SimpleFocusPanel();

  /// Sideways the camera is picked in the title's row; upright, under it.
  @override
  Widget? phoneAbout(BuildContext context, WidgetRef ref) =>
      simpleSideways(context, ref)
      ? const SimpleFocusScopePicker(expand: false)
      : null;

  @override
  Widget get shutter => const SimpleFocusShutter();

  @override
  String? hint(BuildContext context, WidgetRef ref) {
    final action = simpleFocusAction(context, ref);
    // Off without a reason: the rig is being asked.
    final asked = action.onPressed == null && action.whyOff == null;
    return action.running || asked ? null : action.hint;
  }

  @override
  String caption(BuildContext context, WidgetRef ref) => simpleFocusSummary(ref);

  /// The run's frame, measured stars circled, when asked; Manual's Bahtinov
  /// crop, spikes and all; on the guide camera the guider's frames.
  @override
  Widget? frame(WidgetRef ref) {
    if (_onMask(ref)) {
      return ref.watch(bahtinovFocusProvider.select((l) => l.frame == null))
          ? null
          : const SimpleMaskFrame(key: Key('simple-focus-frame'));
    }
    final bytes = ref.watch(simpleFocusScopeProvider) == SimpleFocusScope.guide
        ? ref.watch(guideFocusProvider.select((l) => l.frame))
        // Offsets shows its curve in the panel, no frame (#1675).
        : ref.watch(simpleFocusOffsetsProvider)
        ? null
        : ref.watch(simpleFocusStarsShownProvider)
        ? ref.watch(autofocusLiveProvider.select((l) => l.frame))
        : null;
    return bytes == null ? null : simpleScreenFrame(bytes);
  }

  /// The picture on screen is the Bahtinov mask's.
  static bool _onMask(WidgetRef ref) =>
      ref.watch(simpleFocusScopeProvider) != SimpleFocusScope.guide &&
      !ref.watch(simpleFocusOffsetsProvider) &&
      ref.watch(effectiveFocusMethodProvider) == MainFocusMethod.bahtinov;

  /// Over the mask's whole picture: what a tap on it does.
  @override
  Widget? frameCaption(WidgetRef ref) {
    if (!_onMask(ref)) return null;
    final whole = ref.watch(
      bahtinovFocusProvider.select(
        (l) =>
            l.status.active &&
            l.status.frameCrop == null &&
            l.status.frameWidth > 0,
      ),
    );
    return whole
        ? Builder(
            builder: (context) => SimpleFrameHint(
              key: const Key('simple-mask-star-hint'),
              context.l10n.bahtinovTapStar,
            ),
          )
        : null;
  }

  /// Leaving Manual before Finish asks for the mask to come off (DESIGN.md
  /// Focus; ALP-4982), once Focus has gone.
  @override
  void onLeave(BuildContext context, WidgetRef ref) {
    final bahtinov = ref.read(bahtinovFocusProvider);
    if (!bahtinov.status.hasMeasurement || bahtinov.finished) return;
    final mask = ref.read(bahtinovFocusProvider.notifier);
    final l10n = context.l10n;
    ref
        .read(simpleMessagesProvider.notifier)
        .show(
          SimpleMessageKind.question,
          l10n.bahtinovMaskQuestion,
          detail: l10n.bahtinovMaskQuestionDetail,
          bothLooks: true,
          actions: [
            SimpleMessageAction(l10n.bahtinovNotYet, () {}),
            SimpleMessageAction(
              l10n.bahtinovMaskRemoved,
              () => unawaited(mask.finish()),
            ),
          ],
        );
  }

  /// Only a failure seen happening: Ara keeps its last run until it restarts,
  /// so the first read after a launch or reconnect is old news (ALP-4998).
  @override
  void listen(BuildContext context, WidgetRef ref) {
    ref.listen(
      autofocusLiveProvider.select((l) => (hydrated: l.hydrated, run: l.run)),
      (prev, live) {
        final next = live.run;
        if (prev == null ||
            !prev.hydrated ||
            prev.run.isFailed ||
            !next.isFailed ||
            // An offset calibration's failed filter shows in its results.
            ref.read(filterOffsetCalibrationProvider).isRunning) {
          return;
        }
        ref
            .read(simpleMessagesProvider.notifier)
            .show(
              SimpleMessageKind.error,
              context.l10n.focusCardFailed,
              detail: MainFocusCard.failureText(context.l10n, next),
              origin: SimpleStatusOrigin.focus,
            );
      },
    );
  }
}
