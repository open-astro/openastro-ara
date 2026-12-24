import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/simple_preflight_state.dart';
import '../../state/simple_messages_state.dart';
import 'companion_portrait_shell.dart' show companionSideways;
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
      companionSideways(context, ref) ? const SimpleGuiderState() : null;

  @override
  int phoneColumns(WidgetRef ref) =>
      ref.watch(simpleGuiderViewProvider).wide ? 2 : 1;

  @override
  Widget get shutter => const SimpleGuideShutter();

  @override
  String caption(BuildContext context, WidgetRef ref) => simpleGuideSummary(ref);
}
