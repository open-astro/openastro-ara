import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/simple/companion_portrait_shell.dart' show CompanionStop;
import '../screens/simple/phone_sheet.dart' show phoneIsSideways;
import '../screens/simple/simple_message_pills.dart'
    show StandardWaitingMessages;
import '../screens/simple/simple_shell.dart' show simpleTheme;
import '../state/alarm/local_emergency_stop_state.dart';
import '../theme/ara_colors.dart';
import '../theme/ara_metrics.dart';
import 'page_with_stop.dart' show StopStatusBar;
import 'sky_atlas/over_sky.dart';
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

/// The STOP that [StopUnderWindows] draws over a page of Simple Mode: where the
/// page has its own, and the strip of the screen that windows leave to it
/// (below them, or right of them where the page's bar is at the side; none
/// for a menu).
typedef SimpleStopOver = ({Rect stop, EdgeInsets strip});

/// Null: it draws none.
class SimpleStopOverNotifier extends Notifier<SimpleStopOver?> {
  @override
  SimpleStopOver? build() => null;

  void set(SimpleStopOver? over) => state = over;
}

final simpleStopOverProvider =
    NotifierProvider<SimpleStopOverNotifier, SimpleStopOver?>(
      SimpleStopOverNotifier.new,
    );

/// Emergency Stop while a window is open, for every window in one place.
///
/// In Standard Mode whatever dims the page (a dialog, a sheet, a time picker)
/// gets the room above the bottom bar, and the bar stays lit and usable under
/// it. In Simple Mode STOP stays lit in its place, and the window gets the room
/// above it, or beside it where the page's bar is at the side. A menu dims
/// nothing and keeps the whole screen: there STOP is over it, in Simple Mode.
///
/// It is above the Navigator, so no code that opens a window has to know it,
/// and a window that opens or closes does not end a hold on this Emergency
/// Stop. It shows only over a page that has one: not over the start screens.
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The window turned, or a keyboard came: STOP is in another place.
    if (ref.read(simpleStopOverProvider) != null) _soon();
  }

  /// A frame late: a route can change while the tree builds.
  void _soon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final held = ref.read(emergencyStopHeldProvider);
      final under = ref.read(stopUnderWindowsProvider);
      ref
          .read(stopUnderWindowsProvider.notifier)
          .set(windowObserver.windowOverStop || under && held);
      final over = _simpleStop();
      if (over == null && held) return;
      ref.read(simpleStopOverProvider.notifier).set(over);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Where STOP is on the page that a window or a menu covers. The page itself
  /// lifts it over a keyboard.
  SimpleStopOver? _simpleStop() {
    final covered = windowObserver.simpleStopCovered;
    final stop = covered == null ? null : KeepsFullSize.placeOf(covered);
    if (stop == null) return null;
    final size = MediaQuery.sizeOf(context);
    return (
      stop: stop,
      strip: !windowObserver.windowOnTop
          ? EdgeInsets.zero
          : phoneIsSideways(context)
          ? EdgeInsets.only(right: size.width - stop.left + AraSpace.s8)
          : EdgeInsets.only(bottom: size.height - stop.top + AraSpace.s8),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shown = ref.watch(stopUnderWindowsProvider);
    // One at a time: the look can change under a window.
    final over = shown ? null : ref.watch(simpleStopOverProvider);
    final strip = over?.strip ?? EdgeInsets.zero;
    final beside = strip.right > 0;
    final media = MediaQuery.of(context);
    // The same widgets with and without a window, so the Navigator never moves
    // in the tree (#1111).
    return Stack(
      fit: StackFit.expand,
      children: [
        Flex(
          direction: beside ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _FullSize(
                media: strip == EdgeInsets.zero ? null : media,
                child: MediaQuery(
                  // The bar has the keyboard and the home indicator under it.
                  data: shown || strip.bottom > 0
                      ? media
                            .removeViewInsets(removeBottom: true)
                            .removePadding(removeBottom: true)
                      : beside
                      ? media.removePadding(removeRight: true)
                      : media,
                  child: widget.child,
                ),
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
              )
            else if (strip != EdgeInsets.zero)
              ColoredBox(
                color: AraColors.bgPrimary,
                child: SizedBox(width: strip.right, height: strip.bottom),
              ),
          ],
        ),
        if (over != null)
          Positioned.fromRect(
            rect: over.stop,
            child: Theme(
              data: simpleTheme(Theme.of(context)),
              child: const OverSky(child: CompanionStop.overWindows()),
            ),
          ),
      ],
    );
  }
}

/// The screen as it is without the strip beside STOP, for [KeepsFullSize].
class _FullSize extends InheritedWidget {
  const _FullSize({required this.media, required super.child});

  /// Null: there is no strip.
  final MediaQueryData? media;

  @override
  bool updateShouldNotify(_FullSize old) => media != old.media;
}

/// A page of Simple Mode. It keeps the whole screen while [StopUnderWindows]
/// gives a window over it less room, so nothing on it moves.
class KeepsFullSize extends StatelessWidget {
  const KeepsFullSize({super.key, required this.child});

  final Widget child;

  /// Where [part] is on its page, and so on the screen once the page stands
  /// still: a page that slides in or out does not count.
  static Rect? placeOf(BuildContext part) {
    final box = part.findRenderObject();
    RenderObject? page;
    part.visitAncestorElements((e) {
      if (e.widget is KeepsFullSize) page = e.findRenderObject();
      return page == null;
    });
    if (page == null || box is! RenderBox || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(page),
      Offset.zero & box.size,
    );
  }

  @override
  Widget build(BuildContext context) {
    final whole = context
        .dependOnInheritedWidgetOfExactType<_FullSize>()
        ?.media;
    final size = whole?.size;
    // The same widgets with and without a window: the page keeps its state.
    return OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: size?.width,
      maxWidth: size?.width,
      minHeight: size?.height,
      maxHeight: size?.height,
      child: MediaQuery(
        data: whole ?? MediaQuery.of(context),
        child: child,
      ),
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
