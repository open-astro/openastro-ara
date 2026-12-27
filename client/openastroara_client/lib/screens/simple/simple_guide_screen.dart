import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/guider/guider_state.dart';
import '../../state/guider/guiding_tune_state.dart';
import '../../state/simple_preflight_state.dart';
import '../../state/simple_messages_state.dart';
import 'companion_portrait_shell.dart' show simpleSideways;
import 'simple_guide_panel.dart';
import 'simple_screen.dart';

/// Guide: the Guider panel, the start/stop shutter, the RMS on the chip.
class SimpleGuideScreen extends SimpleScreen {
  const SimpleGuideScreen();

  @override
  SimpleModeScreen get id => SimpleModeScreen.guide;

  @override
  SimpleStatusOrigin get origin => SimpleStatusOrigin.guide;

  @override
  Widget panel(SimpleScreenHost host) =>
      SimpleGuidePanel(onExpertSettings: host.onGuiderPage);

  @override
  Widget? phoneAbout(BuildContext context, WidgetRef ref) =>
      simpleSideways(context, ref) ? const SimpleGuiderState() : null;

  @override
  int phoneColumns(WidgetRef ref) =>
      ref.watch(simpleGuiderViewProvider).wide ? 2 : 1;

  @override
  Widget get shutter => const SimpleGuideShutter();

  /// None either while the Guiding step moves the mount, before the guider
  /// itself does anything; nor in Preflight while guiding waits for the plan:
  /// a tap guides at once, and so moves the mount.
  @override
  String? hint(BuildContext context, WidgetRef ref) =>
      (ref.watch(simpleGuiderPendingProvider) ??
              ref.watch(guiderStatusProvider).value?.isBusy ??
              false) ||
          ref.watch(guidingTuneProvider.select((s) => s.tune.isRunning)) ||
          simplePlanStartsGuiding(ref)
      ? null
      : context.l10n.guideTapShutterShort;

  @override
  String caption(BuildContext context, WidgetRef ref) => simpleGuideSummary(ref);
}
