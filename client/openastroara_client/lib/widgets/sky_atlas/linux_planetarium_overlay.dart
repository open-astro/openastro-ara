import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/planetarium_overlay.dart';
import '../../state/alarm/safety_alarm_state.dart'
    show safetyAlarmShowingProvider;
import '../../state/alarm/flip_alert_state.dart';
import '../../state/app_shell_state.dart';
import '../../state/shutdown_state.dart';
import '../../state/simple_mode_state.dart';
import '../../state/sky_atlas/sky_page_state.dart';
import '../../theme/ara_colors.dart';
import 'over_sky.dart';

/// Route observer that lets the Linux planetarium overlay hide itself when a
/// full-screen route or dialog (Image Library, Stats, Wizard, command palette…)
/// is pushed over the app shell — otherwise the native GTK webview, which is
/// composited *above* Flutter, would punch through the route on top of it.
/// Registered in `main.dart`'s `MaterialApp.navigatorObservers`; harmless on
/// non-Linux platforms (nothing subscribes there).
final RouteObserver<ModalRoute<void>> planetariumRouteObserver = _SkyRoutes();

class _SkyRoutes extends RouteObserver<ModalRoute<void>> {
  /// A window that Ara takes down itself goes this way, not with a pop.
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      didPop(route, previousRoute);
}

/// Linux Planning surface: an in-window placeholder that drives the native
/// WebKitGTK overlay (see `services/planetarium_overlay.dart` and
/// `linux/runner/planetarium_overlay.cc`).
///
/// The widget itself paints only the planetarium's background — the actual sky
/// map is a native webview GTK composites on top of `FlView`. This widget's job
/// is to keep that overlay (a) positioned over this widget's on-screen rect, and
/// (b) visible only while Planning is the active tab, or Simple Mode shows its
/// sky, and no route covers it. What it shows is [skyPageProvider]'s: the
/// webview is never torn down, so the atlas keeps its state.
///
/// Things lie over this widget's rect: in Simple Mode the panels, Switch look,
/// the messages and Emergency Stop, in Standard Mode Stop Mount, a message, the
/// question of Home and the Connect card. The overlay takes the largest part of
/// the rect that none of them is on (see [OverSky]). In Simple Mode the page
/// hears of them as they are from there ([SkyPageNotifier.standsAt]).
class LinuxPlanetariumOverlay extends ConsumerStatefulWidget {
  const LinuxPlanetariumOverlay({super.key});

  @override
  ConsumerState<LinuxPlanetariumOverlay> createState() =>
      _LinuxPlanetariumOverlayState();
}

class _LinuxPlanetariumOverlayState
    extends ConsumerState<LinuxPlanetariumOverlay>
    with WidgetsBindingObserver, RouteAware {
  static const _overlay = PlanetariumOverlay();

  // Planning is tab 0 in AppShell (see [selectedTabIndexProvider]).
  static const _planningTabIndex = 0;

  /// In Standard Mode, how long the room of what went stays free: messages come
  /// one after another, and the sky must not move for each.
  static const _moment = Duration(seconds: 1);

  Rect? _lastBounds;

  /// This widget's own rect when it was last looked at.
  Rect? _lastRoom;

  /// Runs while the sky waits to take room back.
  Timer? _back;
  ModalRoute<void>? _route;
  bool _routeOnTop = false;
  bool? _lastVisible;
  bool _wanted = false;
  bool _inSimple = false;
  bool _following = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The initial geometry, after the first layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pushBounds();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Unsubscribe before re-subscribing: didChangeDependencies can fire with a
    // different ModalRoute instance, and RouteObserver keys subscriptions by route.
    // Without this, `this` could stay bound to a stale route and fire didPushNext/
    // didPopNext (or setState-after-dispose) spuriously.
    planetariumRouteObserver.unsubscribe(this);
    final route = _route = ModalRoute.of(context);
    if (route != null) planetariumRouteObserver.subscribe(this, route);
  }

  /// On its way to the other look: hidden at once, since that look's Emergency
  /// Stop and Switch look may be where the sky was. It shows again in its new
  /// place once that is laid out.
  @override
  void deactivate() {
    _applyVisibility(false);
    _lastRoom = null;
    super.deactivate();
  }

  @override
  void dispose() {
    planetariumRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    // Don't leave the native webview floating once Planning is gone. Fire-and-
    // forget: dispose() can't be async, and the MethodChannel hop is best-effort.
    unawaited(_overlay.setVisible(false));
    super.dispose();
  }

  // Window resize / DPI change → the slot moved or grew; re-push its rect.
  @override
  void didChangeMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pushBounds();
    });
  }

  // A route was pushed over the app shell — hide the overlay so it doesn't show
  // through the route on top. Hide SYNCHRONOUSLY here, not via the post-frame path:
  // the GTK webview is stacked above Flutter's surface by GtkOverlay draw
  // order, so a one-frame deferral would flash the sky map through the
  // covering route. (Hiding is always safe;
  // re-show stays deferred so it honours the isPlanning gate.)
  @override
  void didPushNext() {
    _applyVisibility(false); // immediate hide + keeps _lastVisible in sync
    setState(() => _routeOnTop = true);
  }

  // A route over the app shell went. Ara may have taken it from under another one;
  // else the app shell is frontmost again. The deferred
  // re-show in build() reapplies the correct visibility (isPlanning && !_routeOnTop);
  // a one-frame delay on *show* is invisible, so no synchronous call is needed.
  @override
  void didPopNext() =>
      setState(() => _routeOnTop = !(_route?.isCurrent ?? true));

  // ARA_OVERLAY_DEBUG=1 (with the native side's logging) traces each push.
  static final bool _debug = Platform.environment.containsKey('ARA_OVERLAY_DEBUG');

  /// This widget's rect on the screen; null before it is laid out.
  Rect? _room() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      if (_debug) debugPrint('planetarium_overlay: no box to push');
      return null;
    }
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Where the overlay goes; null when there is no room for it.
  Rect? _place() {
    final room = _room();
    return room == null ? null : clearSky(room);
  }

  void _pushBounds() {
    final rect = _place();
    if (_debug) debugPrint('planetarium_overlay: push $rect (last $_lastBounds)');
    if (rect == null) return;
    if (_inSimple) {
      ref
          .read(skyPageProvider.notifier)
          .standsAt(rect, MediaQuery.sizeOf(context));
    }
    if (rect == _lastBounds) return;
    _lastBounds = rect;
    _overlay.setBounds(rect);
  }

  /// Shows the overlay where it may be now, or hides it. It gives way at once,
  /// and in Standard Mode takes the room back after a [_moment].
  void _sync() {
    if (!_wanted) {
      _applyVisibility(false);
      _lastRoom = null;
      return;
    }
    final room = _room();
    final same = room == _lastRoom;
    _lastRoom = room;
    if (!_inSimple && same && _growsBack()) {
      _back ??= Timer(_moment, _stand);
      return;
    }
    _stand();
  }

  /// Whether what lay over the sky went, and nothing new came.
  bool _growsBack() {
    final to = _place();
    if (to == null) return false;
    final from = _lastBounds;
    return _lastVisible != true ||
        from != null && from != to && to.expandToInclude(from) == to;
  }

  void _stand() {
    _back?.cancel();
    _back = null;
    if (_place() == null) {
      _applyVisibility(false);
      return;
    }
    // Becoming visible: in its place already, never for a moment where it was
    // last. Then show, and push the bounds again even when they match
    // the last push. A resize while Planning was hidden reached the hidden
    // webview, and WebKit kept drawing at the old size until the next bounds
    // change (a dead strip right and bottom, KDE Wayland 2026-10-08).
    if (_lastVisible != true) {
      _pushBounds();
      _applyVisibility(true);
      _lastBounds = null;
    }
    _pushBounds();
  }

  /// What comes or moves over the sky, and what takes room beside it, does not
  /// rebuild this widget, so every frame checks again while the sky shows. It
  /// asks for no frame itself.
  void _follow() {
    if (_following) return;
    _following = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _following = false;
      if (!mounted) return;
      _sync();
      if (_wanted) _follow();
    });
  }

  void _applyVisibility(bool visible) {
    if (!visible) {
      _back?.cancel();
      _back = null;
    }
    if (visible == _lastVisible) return;
    _lastVisible = visible;
    _overlay.setVisible(visible);
  }

  @override
  Widget build(BuildContext context) {
    _inSimple = ref.watch(simpleModeActiveProvider);
    // Simple Mode has no tabs: whatever the full UI's is, the sky shows there
    // when it is asked for.
    final isPlanning =
        _inSimple || ref.watch(selectedTabIndexProvider) == _planningTabIndex;
    _wanted =
        isPlanning &&
        !_routeOnTop &&
        // Simple Mode keeps the sky loaded while it shows a frame, offstage
        // with its tickers off: the native overlay must hide then too.
        TickerMode.valuesOf(context).enabled &&
        // The alarm, the flip alert and the shutdown window lie over every
        // route but are none.
        !ref.watch(safetyAlarmShowingProvider) &&
        ref.watch(flipAlertProvider.select((a) => a == null)) &&
        !ref.watch(shutdownProvider.select((s) => s.open));
    // Geometry and visibility can only be read/applied after this frame lays
    // the slot out.
    _follow();
    // Background only — the live sky map is the native webview on top of this.
    return const ColoredBox(
      color: AraColors.bgPrimary,
      child: SizedBox.expand(),
    );
  }
}
