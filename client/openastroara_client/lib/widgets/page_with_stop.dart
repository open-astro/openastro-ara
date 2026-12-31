import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../screens/simple/phone_page.dart';
import '../screens/simple/simple_message_pills.dart'
    show StandardWaitingMessages;
import '../state/simple_mode_state.dart';
import '../state/simple_preflight_state.dart' show SimplePage;
import '../theme/ara_colors.dart';
import 'emergency_stop_button.dart';
import 'ws_connection_indicator.dart';

/// The route of every page that covers the main screen: the page, with
/// Emergency Stop under it. A page that places its own Stop (Monitor, Tonight's
/// Best) uses a plain [MaterialPageRoute].
class AraPageRoute<T> extends MaterialPageRoute<T> {
  AraPageRoute({
    required WidgetBuilder builder,
    super.fullscreenDialog,
    SimplePage? page,
    IconData? icon,
    String Function(AppLocalizations l10n)? label,
    bool grows = false,
  }) : super(
         builder: (context) => PageWithStop(
           page: page,
           icon: icon,
           label: label?.call(context.l10n),
           grows: grows,
           child: builder(context),
         ),
       );
}

/// [child] over a bar with the Emergency Stop of the look on screen, where
/// that look's main screen has it: Full's status bar, or Simple's own bar, with
/// the menu ([PhonePageFrame]).
class PageWithStop extends ConsumerWidget {
  const PageWithStop({
    super.key,
    this.page,
    this.icon,
    this.label,
    this.grows = false,
    required this.child,
  });

  /// What an upright phone's menu button calls the page ([PhonePageFrame]).
  final SimplePage? page;
  final IconData? icon;
  final String? label;

  /// [PhonePageFrame.grows].
  final bool grows;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(simpleModeActiveProvider)) {
      return PageOverBar(bar: const StopStatusBar(), child: child);
    }
    return PhonePageFrame(
      page: page,
      icon: icon,
      label: label,
      grows: grows,
      child: child,
    );
  }
}

/// [child] (a Scaffold) with [bar] under it, not in it: the page's snackbars
/// come up above the bar, and an on-screen keyboard lifts it. The messages that
/// wait to be read stand between them.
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
            const SafeArea(
              top: false,
              bottom: false,
              child: StandardWaitingMessages(),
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
class StopStatusBar extends ConsumerWidget {
  const StopStatusBar({super.key, this.trailing = const []});

  final List<Widget> trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    // 40px gives `TextButton.icon` enough breathing room at default
    // and 110% text-scale; 32 was clipping the launchers. On a phone or
    // tablet 48, for a 44 px Emergency Stop.
    height: ref.watch(simpleOnComputerProvider) ? 40 : 48,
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
