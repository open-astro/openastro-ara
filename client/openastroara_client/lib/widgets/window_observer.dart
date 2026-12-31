import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';

/// Knows whether a window is open: a route that dims the page under it (a
/// dialog, a bottom sheet, a time picker). A menu dims nothing and is none.
/// It also knows the Emergency Stop of the page under it.
class WindowObserver extends NavigatorObserver with ChangeNotifier {
  final _routes = <Route<dynamic>>[];

  /// Closed, and still fading out over the page.
  final _fading = <Route<dynamic>>{};

  int _stopBars = 0;

  /// A page's bar with Emergency Stop came ([change] 1) or went (-1).
  void stopBar(int change) {
    _stopBars += change;
    notifyListeners();
  }

  /// The flip alert is up: above the Navigator, so it is no route, but a window
  /// as any other.
  bool get alertUp => _alertUp;
  bool _alertUp = false;
  set alertUp(bool up) {
    _alertUp = up;
    notifyListeners();
  }

  /// The STOPs of Simple Mode's pages, the newest last.
  final _simpleStops = <BuildContext>[];

  /// [stop], the STOP of a page in Simple Mode, came or went.
  void simpleStop(BuildContext stop, {required bool here}) {
    here ? _simpleStops.add(stop) : _simpleStops.remove(stop);
    notifyListeners();
  }

  /// The STOP of the page on top in Simple Mode, while a window or a menu is
  /// open over it; else null.
  BuildContext? get simpleStopCovered {
    if (!_alertUp && _fading.isEmpty && _routes.lastOrNull is! PopupRoute) {
      return null;
    }
    final page = _routes.lastWhereOrNull((r) => r is! PopupRoute);
    // The page under it may have a STOP too.
    return _simpleStops.lastWhereOrNull(
      (stop) => stop.mounted && ModalRoute.of(stop) == page,
    );
  }

  /// A window is the screen on top, over a page with an Emergency Stop bar.
  bool get windowOverStop => _stopBars > 0 && windowOnTop;

  /// A window is the screen on top.
  bool get windowOnTop {
    if (_alertUp || _fading.isNotEmpty) return true;
    for (final route in _routes.reversed) {
      if (_isWindow(route)) return true;
      // A menu can be open in the window; a page covers it.
      if (route is! PopupRoute) return false;
    }
    return false;
  }

  static bool _isWindow(Route<dynamic> route) =>
      route is PopupRoute && route.barrierColor != null;

  /// Where a window can be opened from: [context], or the Navigator when
  /// [context] is above it.
  BuildContext openFrom(BuildContext context) =>
      Navigator.maybeOf(context) == null
      ? navigator?.context ?? context
      : context;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // The routes of a Navigator that is gone (one app after another in tests).
    _routes
      ..removeWhere((r) => r.navigator == null)
      ..add(route);
    notifyListeners();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      didRemove(route, previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    if (_isWindow(route)) {
      _fading.add(route);
      unawaited(
        (route as PopupRoute<dynamic>).completed.whenComplete(() {
          _fading.remove(route);
          notifyListeners();
        }),
      );
    }
    notifyListeners();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (newRoute != null && at >= 0) _routes[at] = newRoute;
    notifyListeners();
  }
}

final windowObserver = WindowObserver();
