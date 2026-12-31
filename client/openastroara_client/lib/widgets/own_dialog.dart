import 'package:material_ui/material_ui.dart';

/// A dialog that whoever opened it can take away again: only ever that one,
/// also with another over it.
class OwnDialog {
  Route<void>? _route;

  /// Completes when it is gone, whichever way.
  Future<void> show(
    BuildContext context, {
    bool barrierDismissible = true,
    required WidgetBuilder builder,
  }) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = _route = DialogRoute<void>(
      context: context,
      barrierDismissible: barrierDismissible,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: builder,
    );
    await navigator.push(route);
    if (_route == route) _route = null;
  }

  void close() {
    final route = _route;
    _route = null;
    if (route?.isActive ?? false) route!.navigator?.removeRoute(route);
  }
}
