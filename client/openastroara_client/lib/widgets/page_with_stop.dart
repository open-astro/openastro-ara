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
import 'stop_under_windows.dart';
import 'window_observer.dart';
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
              child: _PageWaitingMessages(),
            ),
            SafeArea(top: false, child: bar),
          ],
        ),
      ),
    ),
  );
}

/// The strip of the page; [StopUnderWindows] draws it while a window is open.
class _PageWaitingMessages extends ConsumerWidget {
  const _PageWaitingMessages();

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(stopUnderWindowsProvider)
      ? const SizedBox.shrink()
      : const StandardWaitingMessages();
}

/// Full's bottom bar: the link to the rig and Emergency Stop (§35.3), then
/// [trailing]. While a window is open [StopUnderWindows] draws it, under the
/// window, and the page's own takes no room.
class StopStatusBar extends ConsumerStatefulWidget {
  const StopStatusBar({super.key, this.trailing = const []})
    : _underWindows = false;

  /// The one of [StopUnderWindows].
  const StopStatusBar.underWindows({super.key})
    : trailing = const [],
      _underWindows = true;

  final List<Widget> trailing;
  final bool _underWindows;

  @override
  ConsumerState<StopStatusBar> createState() => _StopStatusBarState();
}

class _StopStatusBarState extends ConsumerState<StopStatusBar> {
  @override
  void initState() {
    super.initState();
    if (!widget._underWindows) windowObserver.stopBar(1);
  }

  @override
  void dispose() {
    if (!widget._underWindows) windowObserver.stopBar(-1);
    super.dispose();
  }

  // Offstage, not gone: its Emergency Stop may wait for the answer to its own
  // question ("Stop everything now?"), which is a window too.
  @override
  Widget build(BuildContext context) => Offstage(
    offstage: !widget._underWindows && ref.watch(stopUnderWindowsProvider),
    child: _bar(),
  );

  Widget _bar() => Container(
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
        ...widget.trailing,
      ],
    ),
  );
}
