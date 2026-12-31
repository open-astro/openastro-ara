import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Knows whether a window is open: a route that dims the page under it (a
/// dialog, a bottom sheet, a time picker). A menu dims nothing and is none.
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

  /// A window is the screen on top, over a page with an Emergency Stop bar.
  bool get windowOverStop {
    if (_stopBars == 0) return false;
    if (_fading.isNotEmpty) return true;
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
