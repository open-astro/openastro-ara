import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../models/polar_align.dart';
import '../../state/polar_align/polar_align_flow_state.dart';
import '../../state/polar_align/polar_align_routine_state.dart';
import '../../state/polar_align/polar_align_state.dart';
import '../../state/settings/polar_align_settings_state.dart';
import '../../state/simple_messages_state.dart';
import '../../state/simple_preflight_state.dart';
import '../../util/polar_align_error_text.dart';
import 'simple_polar_panel.dart';
import 'simple_screen.dart';

/// Polar align: the flow's panel, its shutter, exposure and Loop/Single on
/// the chip.
class SimplePolarScreen extends SimpleScreen {
  const SimplePolarScreen();

  @override
  SimpleModeScreen get id => SimpleModeScreen.polarAlign;

  @override
  SimpleStatusOrigin get origin => SimpleStatusOrigin.polar;

  @override
  Widget panel(SimpleScreenHost host) => const SimplePolarPanel();

  /// Wide while the bolts are turned, to be read from beside the mount.
  @override
  int phoneColumns(WidgetRef ref) => ref.watch(simplePolarWideProvider) ? 2 : 1;

  /// In the narrow panel the steps are under the title, which leaves them no
  /// room beside it.
  @override
  Widget? phoneSteps(BuildContext context, WidgetRef ref) =>
      ref.watch(simplePolarWideProvider) && simplePolarStepsInTitle(context)
      ? const SimplePolarSteps()
      : null;

  @override
  Widget get shutter => const SimplePolarShutter();

  /// None either while the mount goes to Home for it, or a start is asked.
  @override
  String? hint(BuildContext context, WidgetRef ref) =>
      ref.watch(polarAlignLiveProvider.select((l) => l.isActive)) ||
          ref.watch(polarAlignActionProvider.select((a) => a.busy)) ||
          ref.watch(polarReadyGateProvider).value == PolarReadyGate.goingHome
      ? null
      : context.l10n.polarTapShutter;

  @override
  String caption(BuildContext context, WidgetRef ref) => simplePolarSummary(
    ref.watch(polarAlignSettingsProvider).value,
    context.l10n,
  );

  /// The routine's own camera frames while it runs.
  @override
  Widget? frame(WidgetRef ref) =>
      ref.watch(polarAlignLiveProvider.select((l) => l.isActive))
      ? const SimplePolarFrame()
      : null;

  /// A routine that fails says why on the left, fading like any error
  /// (user, 2026-11-04: not a sticky status pill). Only one of a run that was
  /// being followed, or that the rig tells of (with a reason): a status read
  /// can also find one that ended long before.
  @override
  void listen(BuildContext context, WidgetRef ref) {
    ref.listen(polarAlignLiveProvider, (prev, next) {
      if (prev?.phase == PolarAlignStates.failed ||
          next.phase != PolarAlignStates.failed) {
        return;
      }
      if (prev?.isActive != true && next.errorReason == null) return;
      ref
          .read(simpleMessagesProvider.notifier)
          .show(
            SimpleMessageKind.error,
            context.l10n.polarPhaseFailed,
            detail: polarAlignErrorText(context.l10n, next),
            origin: SimpleStatusOrigin.polar,
          );
    });
  }
}
