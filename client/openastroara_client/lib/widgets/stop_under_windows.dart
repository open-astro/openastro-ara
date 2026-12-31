import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/simple/simple_message_pills.dart'
    show StandardWaitingMessages;
import '../state/alarm/local_emergency_stop_state.dart';
import '../theme/ara_colors.dart';
import 'page_with_stop.dart' show StopStatusBar;
import 'window_observer.dart';

/// Whether [StopUnderWindows] draws the bottom bar now. The bar of the page
/// ([StopStatusBar]) then takes no room, so the page does not move.
class StopUnderWindowsNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool shown) => state = shown;
}

final stopUnderWindowsProvider =
    NotifierProvider<StopUnderWindowsNotifier, bool>(
      StopUnderWindowsNotifier.new,
    );

/// Standard Mode's Emergency Stop while a window is open, for every window in
/// one place: whatever dims the page (a dialog, a sheet, a time picker) gets
/// the room above the bottom bar, and the bar stays lit and usable under it.
///
/// It is above the Navigator, so no code that opens a window has to know it,
/// and a window that opens or closes does not end a hold on this bar. It shows
/// only over a page with a [StopStatusBar]: not over the start screens, and
/// not in Simple Mode.
class StopUnderWindows extends ConsumerStatefulWidget {
  const StopUnderWindows({super.key, required this.child});

  /// The Navigator.
  final Widget child;

  @override
  ConsumerState<StopUnderWindows> createState() => _StopUnderWindowsState();
}

class _StopUnderWindowsState extends ConsumerState<StopUnderWindows> {
  @override
  void initState() {
    super.initState();
    windowObserver.addListener(_soon);
    // It never goes from under a finger.
    ref.listenManual(emergencyStopHeldProvider, (_, _) => _soon());
  }

  @override
  void dispose() {
    windowObserver.removeListener(_soon);
    super.dispose();
  }

  /// A frame late: a route can change while the tree builds.
  void _soon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final held =
          ref.read(stopUnderWindowsProvider) &&
          ref.read(emergencyStopHeldProvider);
      ref
          .read(stopUnderWindowsProvider.notifier)
          .set(windowObserver.windowOverStop || held);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final shown = ref.watch(stopUnderWindowsProvider);
    final media = MediaQuery.of(context);
    // The same widgets with and without the bar, so the Navigator never moves
    // in the tree (#1111).
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: MediaQuery(
            // The bar has the keyboard and the home indicator under it.
            data: shown
                ? media
                      .removeViewInsets(removeBottom: true)
                      .removePadding(removeBottom: true)
                : media,
            child: widget.child,
          ),
        ),
        if (shown)
          Material(
            color: AraColors.bgPanel,
            child: Padding(
              padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
              child: const SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _WaitingMessages(),
                    StopStatusBar.underWindows(),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The messages that wait to be read (a stop that failed), over the bar as on
/// the page. Their × has a tooltip, which needs an Overlay, and the one of the
/// Navigator is not above this.
class _WaitingMessages extends StatelessWidget {
  const _WaitingMessages();

  @override
  Widget build(BuildContext context) => Overlay(
    initialEntries: [
      OverlayEntry(
        canSizeOverlay: true,
        opaque: true,
        builder: (_) => const StandardWaitingMessages(),
      ),
    ],
  );
}
