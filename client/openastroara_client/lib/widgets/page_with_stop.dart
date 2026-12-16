import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/simple/simple_shell.dart'
    show kSimpleStopSize, simpleRailScale;
import '../state/saved_server_state.dart';
import '../state/simple_mode_state.dart';
import '../state/ws/ws_providers.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import 'emergency_stop_button.dart';
import 'ws_connection_indicator.dart';

/// The route of every page that covers the main screen: the page, with
/// Emergency Stop under it. A page that places its own Stop (Monitor, Tonight's
/// Best) uses a plain [MaterialPageRoute].
class AraPageRoute<T> extends MaterialPageRoute<T> {
  AraPageRoute({required WidgetBuilder builder, super.fullscreenDialog})
    : super(builder: (context) => PageWithStop(child: builder(context)));
}

/// [child] over a bar with the Emergency Stop of the look on screen, where
/// that look's main screen has it: Full's status bar, or Simple's square in
/// the bottom right corner.
class PageWithStop extends ConsumerWidget {
  const PageWithStop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(simpleModeActiveProvider)) {
      return PageOverBar(bar: const StopStatusBar(), child: child);
    }
    final stop = kSimpleStopSize * simpleRailScale(context);
    return PageOverBar(
      bar: Align(
        alignment: Alignment.centerRight,
        heightFactor: 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AraSpace.s12,
            vertical: AraSpace.s8,
          ),
          child: SizedBox.square(
            dimension: stop,
            child: EmergencyStopButton(
              compact: true,
              // As on the phone's deck: nothing to stop before the first rig.
              enabled:
                  ref.watch(serverLinkUpProvider) ||
                  ref.watch(activeServerProvider) != null,
            ),
          ),
        ),
      ),
      child: child,
    );
  }
}

/// [child] (a Scaffold) with [bar] under it, not in it: the page's snackbars
/// come up above the bar, and an on-screen keyboard lifts it.
class PageOverBar extends StatelessWidget {
  const PageOverBar({super.key, required this.child, required this.bar});

  final Widget child;
  final Widget bar;

  @override
  Widget build(BuildContext context) => Material(
    color: AraColors.bgPanel,
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: Column(
          children: [
            Expanded(
              child: Builder(
                builder: (context) => MediaQuery.removePadding(
                  context: context,
                  removeBottom: true,
                  child: child,
                ),
              ),
            ),
            SafeArea(top: false, child: bar),
          ],
        ),
      ),
    ),
  );
}

/// Full's bottom bar: the link to the rig and Emergency Stop (§35.3), then
/// [trailing].
class StopStatusBar extends StatelessWidget {
  const StopStatusBar({super.key, this.trailing = const []});

  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) => Container(
    // 40px gives `TextButton.icon` enough breathing room at default
    // and 110% text-scale; 32 was clipping the launchers.
    height: 40,
    decoration: const BoxDecoration(
      color: AraColors.bgPanel,
      border: Border(top: BorderSide(color: AraColors.border)),
    ),
    child: Row(
      children: [
        const SizedBox(width: 8),
        const WsConnectionIndicator(),
        // §35.3 — the big red button lives on the always-visible status
        // bar: reachable in one tap from any tab, exactly when panicking.
        const EmergencyStopButton(),
        ...trailing,
      ],
    ),
  );
}
